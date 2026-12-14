import Foundation

@main
struct NavigationCoreTests {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message: message) }
    }
    struct Failure: Error { let message: String }
    static func point(_ metres: Double, north: Double = 0) -> NavPoint {
        NavPoint(latitude: north / 111_194.9266, longitude: metres / 111_194.9266)
    }
    static func fix(_ metres: Double, north: Double = 0, time: Double, accuracy: Double = 5, speed: Double = 10) -> NavFix {
        NavFix(point: point(metres, north: north), accuracy: accuracy, timestamp: time, speed: speed)
    }
    static func main() throws {
        let plan = try NavPlan(points: [point(0), point(500), point(1_000)], instructions: [
            NavInstruction(text: "Head east", distanceFromStart: 0),
            NavInstruction(text: "Turn right", distanceFromStart: 200),
            NavInstruction(text: "Arrive", distanceFromStart: 1_000)
        ], expectedDuration: 100)
        try check(abs(plan.length - 1_000) < 0.1, "route length in metres")
        try check(abs(plan.match(point(250, north: 10)).distanceFromRoute - 10) < 0.1, "cross-track distance")
        try check(abs(plan.match(point(250)).distanceAlong - 250) < 0.1, "segment projection")
        let dateLine = NavPoint(latitude: 0, longitude: 179.999).distance(to: NavPoint(latitude: 0, longitude: -179.999))
        try check(dateLine > 200 && dateLine < 230, "antimeridian takes short path")
        var tracker = NavigationTracker()
        let first = tracker.update(plan: plan, fix: fix(20, time: 1_000), now: 1_000)!
        try check(abs(first.remaining - 980) < 0.1 && first.instructionIndex == 1, "progress advances to upcoming turn")
        try check(tracker.update(plan: plan, fix: fix(30, time: 1_000), now: 1_000) == nil, "duplicate GPS timestamp ignored")
        try check(tracker.update(plan: plan, fix: fix(40, time: 1_001, accuracy: 100), now: 1_001) == nil, "poor accuracy ignored")
        try check(tracker.update(plan: plan, fix: fix(40, time: 1_001), now: 1_020) == nil, "stale GPS ignored")
        try check(tracker.update(plan: plan, fix: fix(40, time: 1_030), now: 1_020) == nil, "future GPS ignored")
        let backwards = tracker.update(plan: plan, fix: fix(17, time: 1_002), now: 1_002)!
        try check(backwards.traveled == first.traveled, "GPS jitter does not rewind guidance")
        var speech = NavigationSpeechPolicy()
        try check(speech.announcement(plan: plan, progress: first)?.contains("Turn right") == true, "spoken approach instruction")
        try check(speech.announcement(plan: plan, progress: first) == nil, "speech does not repeat per GPS fix")
        var off = NavigationTracker()
        let a = off.update(plan: plan, fix: fix(0, north: 80, time: 1_000), now: 1_000)!
        let b = off.update(plan: plan, fix: fix(0, north: 80, time: 1_003), now: 1_003)!
        let c = off.update(plan: plan, fix: fix(0, north: 80, time: 1_006), now: 1_006)!
        try check(a.isOffRoute && !a.shouldReroute && !b.shouldReroute && c.shouldReroute, "reroute requires sustained evidence")
        try check(speech.announcement(plan: plan, progress: c) == nil, "no turn prompt while off route")
        let d = off.update(plan: plan, fix: fix(0, north: 80, time: 1_009), now: 1_009)!
        try check(!d.shouldReroute, "repeated off-route fixes respect reroute cooldown")
        let recovered = off.update(plan: plan, fix: fix(10, time: 1_010), now: 1_010)!
        try check(!recovered.isOffRoute && !recovered.shouldReroute, "recover from a transient deviation")
        var finish = NavigationTracker()
        let short = try NavPlan(points: [point(0), point(60)], instructions: [], expectedDuration: 10)
        for n in 0..<3 {
            let result = finish.update(plan: short, fix: fix(59, time: Double(1_000 + n), speed: 0), now: Double(1_000 + n))!
            try check(result.arrived == (n == 2), "arrival needs three valid slow fixes")
        }
        var fast = NavigationTracker()
        for n in 0..<4 {
            let result = fast.update(plan: short, fix: fix(59, time: Double(1_000 + n), speed: 20), now: Double(1_000 + n))!
            try check(!result.arrived, "passing destination at road speed is not arrival")
        }
        let loop = try NavPlan(points: [point(0), point(1_000), point(1_000, north: 1_000), point(0, north: 1_000), point(0, north: 2)], instructions: [], expectedDuration: 400)
        var crossing = NavigationTracker()
        let crossed = crossing.update(plan: loop, fix: fix(0, north: 2, time: 1_000, speed: 0), now: 1_000)!
        try check(crossed.traveled < 150 && !crossed.arrived, "nearby destination at route crossing cannot skip whole trip")
        do {
            _ = try NavPlan(points: [point(0), point(0)], instructions: [], expectedDuration: 1)
            throw Failure(message: "degenerate route must be rejected")
        } catch is NavPlan.InvalidRoute {}
        try check(!NavFix(point: point(0), accuracy: -1, timestamp: 1_000, speed: 0).isUsable(now: 1_000), "invalid accuracy rejected")
        try check(!NavFix(point: NavPoint(latitude: .nan, longitude: 0), accuracy: 5, timestamp: 1_000, speed: 0).isUsable(now: 1_000), "invalid coordinates rejected")
        print("PASS NavigationCore: projection, freshness, jitter, speech, off-route hysteresis/cooldown, arrival and route crossings")
    }
}
