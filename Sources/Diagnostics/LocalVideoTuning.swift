import Foundation

enum LocalVideoQuality: String, CaseIterable, Codable, Identifiable, Sendable {
    case smooth, balanced, highQuality
    var id: String { rawValue }
    var title: String {
        switch self { case .smooth: "Smooth"; case .balanced: "Balanced"; case .highQuality: "High Quality" }
    }
}

/// Pure, bounded feedback controller. No queues, timers or background assertions.
struct LocalVideoTuning: Sendable {
    enum Thermal: String, Encodable, Sendable { case nominal, fair, serious, critical }
    struct Profile: Equatable, Sendable {
        let fps: Int
        let longEdge: Int
        let jpegQuality: Double
    }
    struct PressureEvidence: Encodable, Sendable {
        let source: String
        let milliseconds: Double
        let ageMilliseconds: Double
        let budgetMilliseconds: Double
        let failedOrRejected: Bool
        let triggers: [String]
        var explanation: String {
            "\(source): \(triggers.joined(separator: ", ")); cost \(String(format: "%.1f", milliseconds)) ms (budget \(String(format: "%.1f", budgetMilliseconds)) ms), age \(String(format: "%.1f", ageMilliseconds)) ms (pressure above 450 ms)"
        }
    }
    struct TargetChange: Encodable, Identifiable, Sendable {
        let id: Int
        let at: Date
        let fromFPS: Int
        let toFPS: Int
        let kind: String
        let reason: String
        let quality: LocalVideoQuality
        let thermal: Thermal
        let lowPower: Bool
        let pressureEvents: Int
        let evidence: PressureEvidence?
    }
    private(set) var quality: LocalVideoQuality = .balanced
    private(set) var level = 0
    private(set) var thermal: Thermal = .nominal
    private(set) var lowPower = false
    private(set) var encodeMilliseconds: Double?
    private(set) var viewerMilliseconds: Double?
    private(set) var viewerAgeMilliseconds: Double?
    private(set) var reason = "Starting at selected quality"
    private(set) var targetChanges: [TargetChange] = []
    private(set) var lastPressure: PressureEvidence?
    private var lastThrottleCause: String?
    private var changeSequence = 0
    private var lastEvaluationUptime: Double?
    private var lastChange: Double = -.infinity
    private var pressureSamples = 0
    private var healthySince: Double?

    var configuredMaximumFPS: Int {
        switch quality { case .smooth: 15; case .balanced: 12; case .highQuality: 10 }
    }
    var pendingPressureEvents: Int { pressureSamples }
    var healthyRecoverySeconds: Double? {
        guard profile.fps < configuredMaximumFPS, let start = healthySince, let now = lastEvaluationUptime else { return nil }
        return min(12, max(0, now - start))
    }
    private var activeCaps: [String] {
        var result: [String] = []
        if lowPower { result.append("Low Power Mode is on: cap 5 FPS") }
        switch thermal {
        case .nominal: break
        case .fair: result.append("OS thermal state is fair: cap 5 FPS")
        case .serious: result.append("OS thermal state is serious: cap 3 FPS")
        case .critical: result.append("OS thermal state is critical: cap 2 FPS")
        }
        return result
    }
    private var resourceCause: String { "system observation: Low Power Mode=\(lowPower ? "on" : "off"), thermal=\(thermal.rawValue)" }
    var throttleReason: String {
        guard profile.fps < configuredMaximumFPS else { return "At configured maximum; no FPS throttle" }
        var parts = activeCaps
        if let cause = lastThrottleCause {
            parts.append("Adaptive level \(level) retained after: \(cause)")
        }
        parts.append("Recovery needs 12 continuous healthy seconds per step, with nominal thermal state and Low Power Mode off")
        return parts.joined(separator: ". ")
    }
    private mutating func recordChange(from fps: Int, kind: String, reason: String, pressureEvents: Int = 0, evidence: PressureEvidence? = nil) {
        guard fps != profile.fps else { return }
        changeSequence += 1
        targetChanges.append(TargetChange(id: changeSequence, at: .now, fromFPS: fps, toFPS: profile.fps,
                                          kind: kind, reason: reason, quality: quality, thermal: thermal,
                                          lowPower: lowPower, pressureEvents: pressureEvents, evidence: evidence))
        if targetChanges.count > 20 { targetChanges.removeFirst() }
    }

    var profile: Profile {
        let base: Profile
        switch quality {
        case .smooth: base = Profile(fps: 15, longEdge: 960, jpegQuality: 0.70)
        case .balanced: base = Profile(fps: 12, longEdge: 1152, jpegQuality: 0.78)
        case .highQuality: base = Profile(fps: 10, longEdge: 1280, jpegQuality: 0.86)
        }
        var effective = level
        if lowPower || thermal == .fair { effective = max(effective, 2) }
        if thermal == .serious { effective = max(effective, 3) }
        if thermal == .critical { effective = 4 }
        switch effective {
        case 0: return base
        case 1: return Profile(fps: quality == .smooth ? 12 : quality == .balanced ? 10 : 8,
                               longEdge: min(base.longEdge, 1152), jpegQuality: base.jpegQuality - 0.03)
        case 2: return Profile(fps: 5, longEdge: min(base.longEdge, 960), jpegQuality: max(0.64, base.jpegQuality - 0.06))
        case 3: return Profile(fps: 3, longEdge: 854, jpegQuality: 0.64)
        default: return Profile(fps: 2, longEdge: 640, jpegQuality: 0.60)
        }
    }
    mutating func select(_ quality: LocalVideoQuality, uptime: Double) {
        let previousFPS = profile.fps
        self.quality = quality
        level = thermal == .critical ? 4 : thermal == .serious ? 3 : (thermal == .fair || lowPower) ? 2 : 0
        lastChange = uptime
        pressureSamples = 0; healthySince = nil
        encodeMilliseconds = nil; viewerMilliseconds = nil; viewerAgeMilliseconds = nil
        reason = "Selected \(quality.title)"
        lastPressure = nil; lastEvaluationUptime = nil
        lastThrottleCause = activeCaps.isEmpty ? nil : resourceCause
        recordChange(from: previousFPS, kind: "selection", reason: reason + (activeCaps.isEmpty ? "" : "; " + activeCaps.joined(separator: "; ")))
    }
    mutating func conditions(thermal: Thermal, lowPower: Bool) {
        let previousFPS = profile.fps
        if self.thermal != thermal || self.lowPower != lowPower {
            healthySince = nil
            if thermal == .critical { level = 4; reason = "Critical thermal pressure" }
            else if thermal == .serious { level = max(level, 3); reason = "Serious thermal pressure" }
            else if thermal == .fair || lowPower { level = max(level, 2); reason = lowPower ? "Low Power Mode" : "Fair thermal pressure" }
            else { reason = "Waiting for sustained healthy recovery" }
        }
        self.thermal = thermal; self.lowPower = lowPower
        if profile.fps < previousFPS { lastThrottleCause = resourceCause }
        recordChange(from: previousFPS, kind: "system", reason: activeCaps.isEmpty ? reason : activeCaps.joined(separator: "; "))
    }
    mutating func encoded(milliseconds: Double, ageMilliseconds: Double, failed: Bool, uptime: Double) {
        guard valid(milliseconds), valid(ageMilliseconds), uptime.isFinite else { return }
        encodeMilliseconds = average(encodeMilliseconds, milliseconds)
        let budget = 1000 / Double(profile.fps) * 0.75
        let pressure = failed || milliseconds > budget || ageMilliseconds > 450
        let evidence = pressure ? PressureEvidence(source: "encoder", milliseconds: milliseconds, ageMilliseconds: ageMilliseconds,
            budgetMilliseconds: budget, failedOrRejected: failed,
            triggers: (failed ? ["encoding failure/invalid or stale output"] : [])
                + (milliseconds > budget ? ["total encode time exceeded budget"] : [])
                + (ageMilliseconds > 450 ? ["source-to-encoded age exceeded 450 ms"] : [])) : nil
        evaluate(pressure: pressure,
                 healthy: !failed && milliseconds < 1000 / Double(profile.fps) * 0.45 && ageMilliseconds < 250,
                 reason: failed ? "Encoding failed or exceeded frame budget" : "Encoder or source latency", uptime: uptime, evidence: evidence)
    }
    mutating func viewed(milliseconds: Double, ageMilliseconds: Double, rejected: Bool = false, uptime: Double) {
        guard valid(milliseconds), valid(ageMilliseconds), uptime.isFinite else { return }
        viewerMilliseconds = average(viewerMilliseconds, milliseconds)
        viewerAgeMilliseconds = average(viewerAgeMilliseconds, ageMilliseconds)
        let budget = 1000 / Double(profile.fps) * 1.15
        let pressure = rejected || milliseconds > budget || ageMilliseconds > 450
        let evidence = pressure ? PressureEvidence(source: "browser", milliseconds: milliseconds, ageMilliseconds: ageMilliseconds,
            budgetMilliseconds: budget, failedOrRejected: rejected,
            triggers: (rejected ? ["receiver rejected frame"] : [])
                + (milliseconds > budget ? ["fetch/decode time exceeded budget"] : [])
                + (ageMilliseconds > 450 ? ["browser frame age exceeded 450 ms"] : [])) : nil
        evaluate(pressure: pressure,
                 healthy: !rejected && milliseconds < 1000 / Double(profile.fps) * 0.7 && ageMilliseconds < 250,
                 reason: "Browser fetch/decode or frame age", uptime: uptime, evidence: evidence)
    }
    private mutating func evaluate(pressure: Bool, healthy: Bool, reason: String, uptime: Double, evidence: PressureEvidence?) {
        lastEvaluationUptime = uptime
        if pressure {
            lastPressure = evidence
            healthySince = nil; pressureSamples += 1
            if pressureSamples >= 3 && uptime - lastChange >= 2 {
                let previousFPS = profile.fps, count = pressureSamples
                level = min(4, level + 1); lastChange = uptime; pressureSamples = 0; self.reason = reason
                if profile.fps < previousFPS { lastThrottleCause = evidence?.explanation ?? reason }
                recordChange(from: previousFPS, kind: "pressure", reason: "\(count) accumulated encoder/browser pressure events; latest: \(evidence?.explanation ?? reason)", pressureEvents: count, evidence: evidence)
            }
        } else {
            // Recovery requires both recent encoding and browser measurements, preventing
            // a fast encoder from immediately undoing a slow browser's fallback.
            let encodeOK = (encodeMilliseconds ?? .infinity) < 1000 / Double(profile.fps) * 0.45
            let viewerOK = (viewerMilliseconds ?? .infinity) < 1000 / Double(profile.fps) * 0.7
                && (viewerAgeMilliseconds ?? .infinity) < 250
            if healthy && encodeOK && viewerOK && thermal == .nominal && !lowPower {
                if healthySince == nil { healthySince = uptime }
                if uptime - (healthySince ?? uptime) >= 2 { pressureSamples = 0 }
                if uptime - (healthySince ?? uptime) >= 12 && uptime - lastChange >= 12 && level > 0 {
                    let previousFPS = profile.fps
                    level -= 1; lastChange = uptime; healthySince = nil; self.reason = "Sustained healthy encoding and browser delivery"
                    recordChange(from: previousFPS, kind: "recovery", reason: self.reason + " for 12 seconds")
                }
            } else { healthySince = nil }
        }
    }
    private func valid(_ ms: Double) -> Bool { ms.isFinite && (0...60_000).contains(ms) }
    private func average(_ current: Double?, _ value: Double) -> Double { current.map { $0 * 0.8 + value * 0.2 } ?? value }
}
