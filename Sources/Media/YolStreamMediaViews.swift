import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct YolStreamCarAvailability: View {
    @ObservedObject private var car = NavigationDiagnostics.shared
    let source: YolStreamMediaSource

    var body: some View {
        let request = YolStreamCarPlayContent(source: source)
        let reason = YolStreamPlaybackEligibility.navigationBlocker(
            for: request, context: .init(connected: car.connected, supportsVideoPlayback: car.videoCapability)
        )
        Label(reason, systemImage: "info.circle")
            .font(.footnote)
            .foregroundStyle(CarStreamTheme.muted)
    }
}

struct YolStreamLocalVideosView: View {
    @Environment(YolStreamSession.self) private var session
    @State private var address = ""
    @State private var showingFiles = false
    @State private var error: String?
    @State private var showPlayer = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button("Choose MP4 from Files", systemImage: "folder") { showingFiles = true }
                    .buttonStyle(CarStreamButton())
                VStack(alignment: .leading, spacing: 8) {
                    Text("Direct HTTPS media URL").font(.headline)
                    SecureField("MP4 or compatible stream", text: $address)
                        .keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(playURL)
                    Button("Play on iPhone", systemImage: "play.fill", action: playURL)
                        .buttonStyle(CarStreamButton())
                }
                .padding(14).modifier(GlassPanel())
                if session.isPreparingLocalVideo {
                    ProgressView("Copying and checking the selected video…")
                        .accessibilityIdentifier("localVideo.preparing")
                }
                if let probe = session.localVideoProbe {
                    Label(probe.summary, systemImage: "checkmark.circle")
                        .font(.caption).foregroundStyle(CarStreamTheme.muted)
                        .accessibilityIdentifier("localVideo.probe")
                }
                if let diagnostic = session.localImportDiagnostic {
                    Text("Import diagnostic: \(diagnostic)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(CarStreamTheme.danger)
                        .accessibilityIdentifier("localVideo.importDiagnostic")
                }
                if let diagnostic = session.playback.playbackDiagnostic {
                    Text("AVFoundation: \(diagnostic)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(CarStreamTheme.muted)
                        .accessibilityIdentifier("localVideo.playbackDiagnostic")
                }
                if let error { Text(error).foregroundStyle(CarStreamTheme.danger) }
                if session.source == .localVideo, session.selected != nil {
                    Button("Show Current Player", systemImage: "play.rectangle") { showPlayer = true }
                        .buttonStyle(.bordered)
                }
                Button("Copy Local Video Diagnostics", systemImage: "doc.on.doc") {
                    UIPasteboard.general.setItems([["public.utf8-plain-text": session.localVideoDiagnosticReport]],
                                                  options: [.localOnly: true])
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("localVideo.copyDiagnostics")
                YolStreamCarAvailability(source: .localVideo)
            }
            .padding(CarStreamTheme.inset).frame(maxWidth: 620).frame(maxWidth: .infinity)
        }
        .carStreamPage("Local Videos")
        .fileImporter(isPresented: $showingFiles, allowedContentTypes: [.mpeg4Movie]) { result in
            switch result {
            case .success(let url):
                guard url.pathExtension.lowercased() == "mp4" else {
                    error = "Choose an MP4 file."; return
                }
                play(url, name: url.deletingPathExtension().lastPathComponent)
            case .failure(let failure) where (failure as NSError).code == NSUserCancelledError:
                break
            case .failure:
                error = "The selected file couldn’t be opened."
            }
        }
        .navigationDestination(isPresented: $showPlayer) { YolStreamPlayerView() }
    }

    private func playURL() {
        guard let url = YolStreamPlaybackEligibility.directMediaURL(address) else {
            error = "Enter a valid HTTPS URL for the video or stream."; return
        }
        play(url, name: "Direct video")
        if showPlayer { address = "" }
    }

    private func play(_ url: URL, name: String) {
        session.openVideo(url, name: name)
        if let message = session.message { error = message; return }
        error = nil
        showPlayer = true
    }
}

struct YolStreamPlayerView: View {
    @Environment(YolStreamSession.self) private var session
    @State private var fullscreen = false
    @State private var controlsVisible = true
    @State private var selectedInitialChannel = false
    var channel: IPTVChannel?
    var queue: [IPTVChannel] = []

    var body: some View {
        GeometryReader { geometry in
            let height = fullscreen ? geometry.size.height : min(geometry.size.width * 9 / 16, geometry.size.height * 0.6)
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    surface(width: geometry.size.width, height: height)
                    Color.clear.contentShape(.rect)
                        .onTapGesture { controlsVisible.toggle() }
                        .accessibilityLabel("Toggle playback controls")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { controlsVisible.toggle() }
                    if controlsVisible && fullscreen {
                        VStack(spacing: 6) {
                            if let error = session.playback.playbackError {
                                Text(error).font(.footnote).lineLimit(2).foregroundStyle(CarStreamTheme.danger)
                            }
                            transport
                            displayControls
                        }
                        .padding(8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .padding(8)
                    }
                }
                .frame(height: height)
                .clipped()
                if !fullscreen {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(session.selected?.name ?? "No video selected").font(.title2.bold())
                            Text(session.playback.status).foregroundStyle(CarStreamTheme.muted)
                            if session.isPreparingLocalVideo {
                                ProgressView("Preparing local video…")
                                    .accessibilityIdentifier("localVideo.preparing")
                            }
                            if let probe = session.localVideoProbe {
                                Text(probe.summary)
                                    .font(.caption).foregroundStyle(CarStreamTheme.muted)
                                    .accessibilityIdentifier("localVideo.probe")
                            }
                            if let diagnostic = session.localImportDiagnostic {
                                Text("Import diagnostic: \(diagnostic)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(CarStreamTheme.danger)
                                    .accessibilityIdentifier("localVideo.importDiagnostic")
                            }
                            if let diagnostic = session.playback.playbackDiagnostic {
                                Text("AVFoundation: \(diagnostic)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(CarStreamTheme.muted)
                                    .accessibilityIdentifier("localVideo.playbackDiagnostic")
                            }
                            if let error = session.message ?? session.playback.playbackError {
                                Text(error).foregroundStyle(CarStreamTheme.danger)
                                if session.playback.playbackError != nil {
                                    Button("Retry", systemImage: "arrow.clockwise") { session.playback.retry() }
                                        .buttonStyle(.bordered)
                                }
                            }
                            progress
                            transport
                            displayControls
                        }
                        .padding(CarStreamTheme.inset)
                    }
                }
            }
        }
        .background(CarStreamTheme.background)
        .navigationTitle(fullscreen ? "" : "Player")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(fullscreen ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(fullscreen)
        .onAppear(perform: startInitialChannel)
    }

    private func startInitialChannel() {
        guard !selectedInitialChannel, let channel else { return }
        selectedInitialChannel = session.selectChannel(channel, queue: queue)
    }

    private func surface(width: CGFloat, height: CGFloat) -> some View {
        let sideways = !session.quarterTurns.isMultiple(of: 2)
        return PlayerSurface(player: session.playback.player, gravity: session.sizing.gravity)
            .frame(width: sideways ? height : width, height: sideways ? width : height)
            .rotationEffect(.degrees(Double(session.quarterTurns) * 90))
            .frame(width: width, height: height)
            .background(.black).accessibilityHidden(true)
    }

    private var displayControls: some View {
        @Bindable var session = session
        return VStack(alignment: .leading, spacing: 8) {
            Button("Rotate Picture", systemImage: "rotate.right") { session.rotate() }.buttonStyle(.bordered)
            VideoDisplayControls(mode: $session.sizing, fullscreen: $fullscreen) {
                session.stop()
                fullscreen = false
            }
        }
    }

    private var transport: some View {
        YolStreamTransportControls()
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let duration = session.playback.item?.duration.seconds ?? 0
            let time = session.playback.player.currentTime().seconds
            if duration.isFinite, duration > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Slider(value: Binding(get: { time.isFinite ? min(max(0, time), duration) : 0 },
                                          set: { session.seek(to: $0) }), in: 0...duration)
                        .accessibilityLabel("Playback position")
                    Text("\(clock(time)) / \(clock(duration))").monospacedDigit()
                }
            } else if session.playback.item != nil, time.isFinite {
                Text("\(clock(time)) elapsed").monospacedDigit()
            }
        }
        .font(.footnote)
    }

    private func clock(_ seconds: Double) -> String {
        let value = seconds.isFinite ? Int(max(0, min(seconds, 999_999_999))) : 0
        let hours = value / 3_600
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, value / 60 % 60, value % 60)
                         : String(format: "%d:%02d", value / 60, value % 60)
    }
}

struct YolStreamTransportControls: View {
    @Environment(YolStreamSession.self) private var session

    var body: some View {
        let playing = session.playback.playbackState == .playing || session.playback.waiting
        ViewThatFits(in: .horizontal) {
            HStack { buttons(playing: playing) }
            VStack(alignment: .leading) { buttons(playing: playing) }
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder private func buttons(playing: Bool) -> some View {
        if session.source == .iptv {
            Button("Previous", systemImage: "backward.end.fill") { session.advance(-1) }
                .disabled(session.index == 0)
        }
        Button(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill") {
            session.togglePlayback()
        }
        .disabled(session.selected == nil)
        if session.source == .iptv {
            Button("Next", systemImage: "forward.end.fill") { session.advance(1) }
                .disabled(session.index + 1 >= session.queue.count)
        }
        Button("Stop", systemImage: "stop.fill") { session.stop() }.disabled(session.source == nil)
    }
}

struct YolStreamRemoteView: View {
    @Environment(YolStreamSession.self) private var session
    @ObservedObject private var car = NavigationDiagnostics.shared
    @ObservedObject var navigation: NavigationModel
    let backToMap: () -> Void

    var body: some View {
        @Bindable var session = session
        List {
            Section("Session") {
                LabeledContent("Source", value: session.source?.rawValue ?? "None")
                LabeledContent("Presentation", value: session.destination)
                LabeledContent("Navigation", value: navigation.phase.rawValue.capitalized)
                if let source = session.source {
                    if session.selected != nil {
                        Text(session.selected?.name ?? "").font(.headline)
                        Text(session.playback.status)
                        YolStreamTransportControls()
                        NavigationLink("Show Player") { YolStreamPlayerView() }
                        Picker("Sizing", selection: $session.sizing) {
                            ForEach(VideoDisplayMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Button("Rotate Picture", systemImage: "rotate.right") { session.rotate() }
                    } else if source == .browser {
                        Button("Stop Browser Media", systemImage: "stop.fill") { session.stop() }
                    }
                    if let message = session.message ?? session.playback.playbackError {
                        Text(message).foregroundStyle(CarStreamTheme.danger)
                    }
                }
            }
            Section("Choose Source") {
                NavigationLink(value: YolStreamFeature.youtube) { Label("Browser", systemImage: "globe") }
                NavigationLink(value: YolStreamFeature.iptv) { Label("IPTV", systemImage: "play.tv") }
                NavigationLink(value: YolStreamFeature.localVideos) { Label("Local Videos", systemImage: "film") }
            }
            Section {
                Button("Back to Map", systemImage: "map") {
                    session.stop()
                    car.returnToMap?()
                    backToMap()
                }
            }
        }
        .carStreamPage("Phone Remote")
    }
}
