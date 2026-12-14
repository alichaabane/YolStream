import AVFoundation
import Combine
import SwiftUI

@main
struct YolStreamApp: App {
    @State private var session = YolStreamSession.shared
    @State private var path = NavigationPath()
    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $path) {
                NavigationLabDashboardView(model: session.navigation, backToMap: { path = NavigationPath([YolStreamFeature.navigation]) })
            }
            .environment(session).environment(session.library)
            .tint(CarStreamTheme.cyan).preferredColorScheme(.dark)
            .onChange(of: session.playback.playbackState) { _, _ in session.recordPlayingChannel() }
            .onChange(of: session.playback.waiting) { _, _ in session.recordPlayingChannel() }
            .onChange(of: session.playback.item) { _, item in
                if item == nil { session.releaseFinishedItem() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
                if (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                    session.pauseForInterruption()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
                if (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    let previous = note.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
                    let current = AVAudioSession.sharedInstance().currentRoute
                    if PlaybackRouteChangePolicy.shouldPauseAfterRouteLoss(
                        previous: previous?.outputs.map(Self.audioOutput) ?? [],
                        current: current.outputs.map(Self.audioOutput)) {
                        session.pauseForInterruption()
                    }
                }
            }
        }
    }

    private static func audioOutput(_ port: AVAudioSessionPortDescription) -> PlaybackRouteChangePolicy.Output {
        switch port.portType {
        case .carAudio: .car(port.uid)
        case .airPlay: .airPlay(port.uid)
        case .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: .personal
        default: .other
        }
    }
}
