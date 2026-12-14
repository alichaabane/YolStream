import Foundation

@main
struct NavigationMenuTests {
    struct Failure: Error { let message: String }
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message: message) }
    }

    @MainActor static func main() throws {
        try check(YolStreamFeature.allCases == [.navigation, .iptv, .youtube, .localVideos],
                  "the phone dashboard adds local videos after the original features")
        try check(YolStreamFeature.allCases.map(\.navigationCarPlayDestination) == [.map, .iPhoneOnly, .iPhoneOnly, .iPhoneOnly],
                  "the dashboard exposes a map action and marks each media feature as iPhone-only")
        try check(YolStreamFeature.allCases.map { $0.carPlayTitleVariants.first } ==
                  ["Navigation", "IPTV", "YouTube / Browser", "Local Videos"],
                  "feature metadata distinguishes navigation from phone destinations")
        try check(YolStreamFeature.youtube.title == "Browser",
                  "the phone dashboard names the web feature Browser")
        typealias Context = YolStreamPlaybackEligibility.NavigationContext
        let ready = Context(connected: true, supportsVideoPlayback: true)
        let offlineContext = Context(connected: false)
        func blocker(_ content: YolStreamCarPlayContent, _ context: Context) -> String {
            YolStreamPlaybackEligibility.navigationBlocker(for: content, context: context)
        }
        let browserPage = YolStreamCarPlayContent(source: .browser)
        let browserVideo = YolStreamCarPlayContent(source: .browser, browserPlaysDirectVideo: true)
        try check(browserPage == .browserPage && browserVideo == .browserVideo && browserVideo.mediaSource == .browser,
                  "browser pages and direct video are distinct presentation requests")
        let media = YolStreamMediaSource.allCases.map { YolStreamCarPlayContent(source: $0) } + [browserVideo, .screenCapture]
        for content in media {
            try check(blocker(content, offlineContext) == "CarPlay is disconnected.", "disconnection gates every request")
            try check(blocker(content, ready).contains("no authorized"),
                      "map presentation readiness never permits phone media")
        }
        try check(Set(media.map { blocker($0, ready) }).count == media.count,
                  "every unsupported content type reports its own reason")
        for capability: Bool? in [nil, false, true] {
            let context = Context(connected: true, supportsVideoPlayback: capability)
            for content in media {
                try check(blocker(content, context).contains("no authorized"),
                          "unknown, unsupported or supported video capability cannot authorize navigation media")
            }
        }
        try check(YolStreamPlaybackEligibility.directMediaURL("http://example.com/clip.mp4") == nil,
                  "manual direct links require HTTPS")
        try check(YolStreamPlaybackEligibility.directMediaURL("https://user@example.com/clip.mp4") == nil,
                  "URL authority credentials are rejected")
        try check(YolStreamPlaybackEligibility.isBrowserDirectMedia(URL(string: "https://example.com/a.MP4?v=1")!),
                  "a direct video link can be offered to the phone player")
        try check(!YolStreamPlaybackEligibility.isBrowserDirectMedia(URL(string: "https://m.youtube.com/watch?v=1")!),
                  "an ordinary page is never treated as a direct media item")
        // Gate actual asynchronous UI operations, not a second model of a trip.
        var gate = NavigationMenuTransition()
        try check(gate.begin() == nil, "disconnected menu actions are ignored")
        gate.connect()
        for _ in 0..<20 {
            let open = gate.begin()!
            try check(gate.begin() == nil, "rapid repeated taps cannot present a second menu")
            try check(!gate.finish(UUID()), "unrelated completion cannot unlock a transition")
            try check(gate.finish(open), "a completed or failed UI operation releases the gate")
            let close = gate.begin()!
            try check(gate.finish(close), "closing the menu releases the same presentation gate")
        }
        let stale = gate.begin()!
        gate.disconnect(); gate.connect()
        let current = gate.begin()!
        try check(!gate.finish(stale) && gate.begin() == nil, "old scene completion cannot unlock a reconnected scene")
        try check(gate.finish(current), "new scene operation still completes")
        try check(NavigationDestinationDecision.decide(guiding: true, currentRevision: 2, confirmedRevision: nil) == .requestConfirmation,
                  "active trip can never be replaced without consent")
        try check(NavigationDestinationDecision.decide(guiding: true, currentRevision: 2, confirmedRevision: 2) == .replaceAndPreview,
                  "confirmed replacement prepares a preview")
        try check(NavigationDestinationDecision.decide(guiding: true, currentRevision: 3, confirmedRevision: 2) == .requestConfirmation,
                  "consent for an earlier route cannot stop a changed trip")
        try check(NavigationDestinationDecision.decide(guiding: false, currentRevision: 2, confirmedRevision: nil) == .preview,
                  "idle selection prepares preview without starting guidance")
        try check(NavigationDestinationDecision.decide(guiding: false, currentRevision: 3, confirmedRevision: 2) == .preview,
                  "trip ending while alert is visible does not stop a later inactive route")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.json")
        let history = NavigationRecentDestinations(fileURL: url)
        func destination(_ index: Int, name: String? = nil, time: Double? = nil) -> RecentNavigationDestination {
            RecentNavigationDestination(name: name ?? "Place \(index)", subtitle: "Test address", latitude: 40 + Double(index) / 100,
                                        longitude: 20, lastStarted: Date(timeIntervalSince1970: time ?? Double(index)))
        }
        try check(history.destinations.isEmpty, "new store is genuinely empty")
        for index in 1...12 { history.record(destination(index)) }
        try check(history.destinations.count == 10 && history.destinations.first?.name == "Place 12", "keep ten most recently started destinations")
        let loaded = NavigationRecentDestinations(fileURL: url)
        try check(loaded.destinations == history.destinations, "history survives process/store recreation")
        loaded.record(destination(5, name: "Renamed place", time: 50))
        try check(loaded.destinations.count == 10 && loaded.destinations.first?.name == "Renamed place", "deduplicate same coordinates including a renamed destination")
        try check(loaded.destinations.filter { $0.latitude == destination(5).latitude }.count == 1, "duplicates do not consume a history slot")
        loaded.record(.init(name: "Invalid", subtitle: "", latitude: .nan, longitude: 20, lastStarted: .now))
        try check(loaded.destinations.count == 10, "invalid coordinates are rejected")
        try check(loaded.clear() && NavigationRecentDestinations(fileURL: url).destinations.isEmpty, "clear history persists across reload")
        try Data("unreadable history".utf8).write(to: url)
        let corrupt = NavigationRecentDestinations(fileURL: url)
        corrupt.record(destination(1))
        let preserved = try Data(contentsOf: url)
        try check(corrupt.errorMessage != nil && preserved == Data("unreadable history".utf8),
                  "corrupt history is reported and never silently overwritten")
        try check(corrupt.clear(), "explicit clear can reset corrupt history")
        corrupt.record(destination(2))
        try check(corrupt.errorMessage == nil && NavigationRecentDestinations(fileURL: url).destinations.count == 1,
                  "recording resumes after explicit reset")
        let blocked = directory.appendingPathComponent("not-a-directory")
        try Data().write(to: blocked)
        let unsaved = NavigationRecentDestinations(fileURL: blocked.appendingPathComponent("history.json"))
        unsaved.record(destination(3))
        try check(unsaved.destinations.count == 1 && unsaved.errorMessage != nil, "write failure retains usable session history and reports the failure")

        let empty = NavigationMenuContent.routeItems(destination: nil, distance: nil, remainingTime: nil, nextManeuver: nil)
        try check(empty.count == 1 && empty[0].title == "No route", "route-details empty state offers search rather than fictitious values")
        let route = NavigationMenuContent.routeItems(destination: "Station", distance: 1_500, remainingTime: 125, nextManeuver: "Turn right")
        try check(route.count == 4 && route[0].detail == "Station" && route[2].title.contains("Estimated"), "route details use supplied state and label estimates")
        try check(route[2].detail == "About 3 min" && route[3].detail == "Turn right", "route values and next maneuver are presented")
        let waiting = NavigationMenuContent.routeItems(destination: "Station", distance: .nan, remainingTime: nil, nextManeuver: nil)
        try check(waiting[1].detail == "Not available" && waiting[3].detail == "Not available yet", "missing or invalid route values are explicit")
        try check(NavigationMenuContent.gps(accuracy: nil, age: nil, usable: false) == "No valid location fix", "diagnostics handle unavailable GPS")
        try check(NavigationMenuContent.gps(accuracy: 5, age: 90, usable: false).contains("not usable"), "stale fix is not presented as usable")
        try check(NavigationMenuContent.gps(accuracy: -1, age: 0, usable: false) == "No valid location fix", "invalid GPS accuracy is rejected")
        let offline = NavigationMenuContent.readiness(connected: false, configured: true, windowAvailable: false)
        try check(offline[0].detail == "Disconnected" && offline[2].detail == "Not available", "scene configuration alone is never a connection or rendering success")
        print("PASS NavigationMenu: repeat presentation, reconnect isolation, consent, persistent bounded history, corruption/write errors, route details and disconnected/GPS diagnostics")
    }
}
