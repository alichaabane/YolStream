import Foundation

enum YolStreamMediaSource: String, CaseIterable, Identifiable {
    case browser = "Browser"
    case iptv = "IPTV"
    case localVideo = "Local Videos"

    var id: Self { self }
}

enum YolStreamCarPlayContent: Equatable {
    case browserPage
    case browserVideo
    case iptvChannel
    case localVideo
    case screenCapture

    init(source: YolStreamMediaSource, browserPlaysDirectVideo: Bool = false) {
        switch source {
        case .browser: self = browserPlaysDirectVideo ? .browserVideo : .browserPage
        case .iptv: self = .iptvChannel
        case .localVideo: self = .localVideo
        }
    }

    var mediaSource: YolStreamMediaSource? {
        switch self {
        case .browserPage, .browserVideo: .browser
        case .iptvChannel: .iptv
        case .localVideo: .localVideo
        case .screenCapture: nil
        }
    }
}

enum YolStreamPlaybackEligibility {
    struct NavigationContext {
        let connected: Bool
        var supportsVideoPlayback: Bool? = nil
    }

    static func navigationBlocker(for content: YolStreamCarPlayContent, context: NavigationContext) -> String {
        guard context.connected else { return "CarPlay is disconnected." }
        let capability = capabilityDetail(context.supportsVideoPlayback)
        switch content {
        case .browserPage:
            return "The Navigation scene has no authorized surface for browser pages, including YouTube. The receiver reports native video playback as \(capability)."
        case .browserVideo:
            return "The Navigation scene has no authorized destination for video opened from the browser. The receiver reports native video playback as \(capability)."
        case .iptvChannel:
            return "The Navigation scene has no authorized IPTV video destination. The receiver reports native video playback as \(capability)."
        case .localVideo:
            return "The Navigation scene has no authorized destination for local or direct video. The receiver reports native video playback as \(capability)."
        case .screenCapture:
            return "The Navigation scene has no authorized destination for screen sharing. The receiver reports native video playback as \(capability)."
        }
    }

    static func capabilityDetail(_ supported: Bool?) -> String {
        switch supported {
        case .some(true): return "supported"
        case .some(false): return "not supported"
        case .none: return "unknown"
        }
    }

    static func directMediaURL(_ input: String) -> URL? {
        guard let parts = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }

    static func isBrowserDirectMedia(_ url: URL) -> Bool {
        directMediaURL(url.absoluteString) != nil && ["mp4", "m3u8"].contains(url.pathExtension.lowercased())
    }
}

/// Features shared by the iPhone dashboard and the Navigation edition's CarPlay menu.
enum YolStreamFeature: String, CaseIterable {
    case navigation
    case iptv
    case youtube
    case localVideos

    var mediaSource: YolStreamMediaSource? {
        switch self {
        case .navigation: nil
        case .iptv: .iptv
        case .youtube: .browser
        case .localVideos: .localVideo
        }
    }

    enum NavigationCarPlayDestination: Equatable {
        case map
        case iPhoneOnly
    }

    /// Eligibility belongs to this edition, independent of the connected receiver's capabilities.
    var navigationCarPlayDestination: NavigationCarPlayDestination {
        switch self {
        case .navigation: .map
        case .iptv, .youtube, .localVideos: .iPhoneOnly
        }
    }

    var carPlayTitleVariants: [String] {
        switch self {
        case .navigation: [title, "Map"]
        case .youtube: ["YouTube / Browser", title]
        case .iptv, .localVideos: [title]
        }
    }

    var title: String {
        switch self {
        case .navigation: "Navigation"
        case .iptv: "IPTV"
        case .youtube: "Browser"
        case .localVideos: "Local Videos"
        }
    }

    var symbol: String {
        switch self {
        case .navigation: "map.fill"
        case .iptv: "play.tv.fill"
        case .youtube: "globe"
        case .localVideos: "film"
        }
    }
}
