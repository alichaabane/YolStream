import Foundation

@main
struct PlaybackRouteChangePolicyTests {
    static func main() throws {
        typealias Output = PlaybackRouteChangePolicy.Output
        let car = Output.car("car-a")
        let airPlay = Output.airPlay("speaker-a")
        let replacementRoutes: [[Output]] = [[], [.other], [.personal], [.car("car-b")], [.airPlay("speaker-b")]]
        for destination in [car, airPlay] {
            try check(!PlaybackRouteChangePolicy.shouldPauseAfterRouteLoss(
                previous: [destination, .other], current: [destination]),
                "removing another peripheral preserves the same identified external audio output")
            for current in replacementRoutes {
                try check(PlaybackRouteChangePolicy.shouldPauseAfterRouteLoss(previous: [destination], current: current),
                          "removed or replaced output pauses without automatically starting a new destination")
            }
            try check(PlaybackRouteChangePolicy.shouldPauseAfterRouteLoss(previous: [.personal, destination], current: [destination]),
                      "headphone privacy takes priority even when external audio remains")
            try check(PlaybackRouteChangePolicy.shouldPauseAfterRouteLoss(previous: [], current: [destination]),
                      "missing previous route is conservative")
            try check(PlaybackRouteChangePolicy.shouldPauseAfterRouteLoss(previous: [.personal], current: [destination]),
                      "new car or AirPlay output does not override headphone removal")
        }
        for unidentified in [Output.car(""), .airPlay("")] {
            try check(PlaybackRouteChangePolicy.shouldPauseAfterRouteLoss(previous: [unidentified], current: [unidentified]),
                      "an empty UID cannot establish continuity")
        }
        try check(PlaybackRouteChangePolicy.shouldPauseAfterRouteLoss(previous: [.car("same")], current: [.airPlay("same")]),
                  "equal identifiers on different port types are not the same route")
        try check(PlaybackRouteChangePolicy.shouldPauseAfterRouteLoss(previous: [.other], current: [.other]),
                  "speaker and unknown-device loss retain existing pause behavior")

        print("PASS audio route continuity: stable external outputs, removal, replacement, unknown routes and headphone privacy")
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw NSError(domain: "PlaybackRouteChangePolicyTests", code: 1,
                                       userInfo: [NSLocalizedDescriptionKey: message]) }
    }
}
