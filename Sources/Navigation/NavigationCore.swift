import Foundation

// Platform-independent geometry and guidance decisions. No location, UI, or signing APIs.
struct NavPoint: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
    var isValid: Bool { latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180 }
    private func longitudeDelta(to other: NavPoint) -> Double {
        let d = other.longitude - longitude
        return d > 180 ? d - 360 : d < -180 ? d + 360 : d
    }
    func vector(to other: NavPoint) -> (x: Double, y: Double) {
        let radians = Double.pi / 180
        return (longitudeDelta(to: other) * radians * cos((latitude + other.latitude) * radians / 2) * 6_371_000,
                (other.latitude - latitude) * radians * 6_371_000)
    }
    func distance(to other: NavPoint) -> Double {
        let v = vector(to: other)
        return hypot(v.x, v.y)
    }
}

struct NavInstruction: Equatable, Sendable {
    let text: String
    let distanceFromStart: Double
}

struct NavPlan: Sendable {
    struct Match: Sendable {
        let distanceAlong: Double
        let distanceFromRoute: Double
    }
    let points: [NavPoint]
    let cumulative: [Double]
    let instructions: [NavInstruction]
    let expectedDuration: Double
    var length: Double { cumulative.last ?? 0 }

    init(points: [NavPoint], instructions: [NavInstruction], expectedDuration: Double) throws {
        guard points.count >= 2, points.allSatisfy(\.isValid),
              expectedDuration.isFinite, expectedDuration >= 0 else { throw InvalidRoute() }
        var cumulative = [0.0]
        for i in 1..<points.count { cumulative.append(cumulative[i - 1] + points[i - 1].distance(to: points[i])) }
        guard cumulative.last! > 1,
              instructions.allSatisfy({ $0.distanceFromStart.isFinite && $0.distanceFromStart >= 0 }) else { throw InvalidRoute() }
        self.points = points
        self.cumulative = cumulative
        self.instructions = instructions.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.distanceFromStart < $1.distanceFromStart }
        self.expectedDuration = expectedDuration
    }

    // Search only the reachable corridor, avoiding jumps at loops/parallel roads.
    func match(_ point: NavPoint, minimum: Double = 0, maximum: Double = .infinity) -> Match {
        var best = Match(distanceAlong: 0, distanceFromRoute: .infinity)
        for i in 1..<points.count {
            let start = cumulative[i - 1], end = cumulative[i], length = end - start
            guard length > 0, end >= minimum, start <= maximum else { continue }
            let line = points[i - 1].vector(to: points[i])
            let v = points[i - 1].vector(to: point)
            let fraction = (v.x * line.x + v.y * line.y) / (line.x * line.x + line.y * line.y)
            let lower = max(0, (minimum - start) / length)
            let upper = min(1, (maximum - start) / length)
            let t = min(upper, max(lower, fraction))
            let distance = hypot(v.x - t * line.x, v.y - t * line.y)
            if distance < best.distanceFromRoute {
                best = Match(distanceAlong: start + t * length, distanceFromRoute: distance)
            }
        }
        return best
    }
    struct InvalidRoute: Error {}
}

struct NavFix: Sendable {
    let point: NavPoint
    let accuracy: Double
    let timestamp: TimeInterval
    let speed: Double
    func isUsable(now: TimeInterval) -> Bool {
        point.isValid && accuracy.isFinite && accuracy >= 0 && accuracy <= 40
            && timestamp.isFinite && now - timestamp <= 10 && timestamp - now <= 2
    }
}

struct NavProgress: Equatable, Sendable {
    let traveled: Double
    let remaining: Double
    let remainingTime: Double
    let instructionIndex: Int?
    let distanceToInstruction: Double
    let distanceFromRoute: Double
    let isOffRoute: Bool
    let shouldReroute: Bool
    let arrived: Bool
}

struct NavigationTracker: Sendable {
    private(set) var traveled = 0.0
    private var lastTimestamp: TimeInterval?
    private var offRouteSince: TimeInterval?
    private var offRouteCount = 0
    private var arrivalCount = 0
    private var lastReroute: TimeInterval?

    mutating func update(plan: NavPlan, fix: NavFix, now: TimeInterval) -> NavProgress? {
        guard fix.isUsable(now: now), lastTimestamp.map({ fix.timestamp > $0 }) ?? true else { return nil }
        let elapsed = lastTimestamp.map { min(10, fix.timestamp - $0) } ?? 1
        lastTimestamp = fix.timestamp
        let speed = fix.speed.isFinite ? min(70, max(0, fix.speed)) : 0
        let advance = max(150, speed * elapsed + 60)
        let match = plan.match(fix.point, minimum: max(0, traveled - 100), maximum: min(plan.length, traveled + advance))
        let offRoute = match.distanceFromRoute > max(45, fix.accuracy * 1.5) || match.distanceAlong < traveled - 45
        if offRoute {
            offRouteSince = offRouteSince ?? fix.timestamp
            offRouteCount += 1
        } else {
            offRouteSince = nil; offRouteCount = 0
            traveled = max(traveled, match.distanceAlong)
        }
        let remaining = max(0, plan.length - traveled)
        let nearDestination = fix.point.distance(to: plan.points.last!) <= 30
        // A route crossing near the destination must not count as arrival.
        if !offRoute && remaining <= 50 && nearDestination && fix.speed.isFinite && fix.speed >= 0 && fix.speed <= 4 {
            arrivalCount += 1
        } else { arrivalCount = 0 }
        let cooldownPassed = lastReroute.map { fix.timestamp - $0 >= 20 } ?? true
        let reroute = offRouteCount >= 3 && fix.timestamp - (offRouteSince ?? fix.timestamp) >= 5 && cooldownPassed
        if reroute { lastReroute = fix.timestamp }
        let index = plan.instructions.firstIndex { $0.distanceFromStart >= traveled - 12 }
        return NavProgress(traveled: traveled, remaining: remaining,
                           remainingTime: plan.expectedDuration * remaining / plan.length,
                           instructionIndex: index,
                           distanceToInstruction: index.map { max(0, plan.instructions[$0].distanceFromStart - traveled) } ?? remaining,
                           distanceFromRoute: match.distanceFromRoute, isOffRoute: offRoute,
                           shouldReroute: reroute, arrived: arrivalCount >= 3)
    }
}

struct NavigationSpeechPolicy {
    private var delivered = Set<String>()
    mutating func reset() { delivered.removeAll() }
    mutating func announcement(plan: NavPlan, progress: NavProgress) -> String? {
        guard !progress.isOffRoute, !progress.arrived, let i = progress.instructionIndex else { return nil }
        let d = progress.distanceToInstruction
        guard d <= 250 else { return nil }
        let stage = d <= 50 ? "now" : "approach"
        guard delivered.insert("\(i):\(stage)").inserted else { return nil }
        if stage == "now" { return plan.instructions[i].text }
        return "In \(Int(d / 10) * 10) metres, \(plan.instructions[i].text)"
    }
}
