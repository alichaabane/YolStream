/// An old-device notification can concern an input or another peripheral while
/// the existing car output remains connected. Keep that playback undisturbed,
/// but retain the pause on private-output loss or an unknown/replaced route.
/// This decides only whether to pause; it never starts playback or grants video.
enum PlaybackRouteChangePolicy {
    enum Output: Equatable, Sendable {
        case car(String), airPlay(String), personal, other
    }

    static func shouldPauseAfterRouteLoss(previous: [Output], current: [Output]) -> Bool {
        guard !previous.contains(.personal) else { return true }
        return !previous.contains { output in
            switch output {
            case .car(let uid), .airPlay(let uid):
                return !uid.isEmpty && current.contains(output)
            case .personal, .other:
                return false
            }
        }
    }
}
