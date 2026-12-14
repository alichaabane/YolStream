import Foundation

@main
struct LocalVideoTuningTests {
    static func main() throws {
        for (quality, fps, edge, jpeg) in [(LocalVideoQuality.smooth, 15, 960, 0.70), (.balanced, 12, 1152, 0.78), (.highQuality, 10, 1280, 0.86)] {
            var tuning = LocalVideoTuning()
            tuning.select(quality, uptime: 0)
            try check(tuning.profile == .init(fps: fps, longEdge: edge, jpegQuality: jpeg), "selected quality profile")
            // A slow browser must back off even with a fast encoder between every reply.
            for second in 1...3 {
                tuning.encoded(milliseconds: 10, ageMilliseconds: 20, failed: false, uptime: Double(second))
                tuning.viewed(milliseconds: 300, ageMilliseconds: 600, uptime: Double(second))
            }
            try check(tuning.profile.fps == (quality == .smooth ? 12 : quality == .balanced ? 10 : 8) && tuning.level == 1, "slow receiver lowers rate/detail")
            for index in 1...500 {
                let time = 3 + Double(index) / 10
                tuning.encoded(milliseconds: 5, ageMilliseconds: 15, failed: false, uptime: time)
                tuning.viewed(milliseconds: 10, ageMilliseconds: 20, uptime: time)
                if index == 10 { try check(tuning.level == 1, "no immediate oscillation on brief improvement") }
            }
            try check(tuning.level == 0 && tuning.profile.fps == fps, "sustained good delivery recovers selected profile")
            tuning.conditions(thermal: .serious, lowPower: false)
            try check(tuning.profile.fps == 3 && tuning.profile.longEdge == 854, "serious thermal cap")
            tuning.conditions(thermal: .nominal, lowPower: false)
            try check(tuning.profile.fps == 3, "cooling does not immediately increase work")
            tuning.conditions(thermal: .critical, lowPower: false)
            try check(tuning.profile.fps == 2 && tuning.profile.longEdge == 640, "critical thermal cap")
            tuning.select(quality, uptime: 100)
            try check(tuning.profile.fps == 2, "quality selection cannot override heat cap")
            tuning.conditions(thermal: .nominal, lowPower: true)
            tuning.select(quality, uptime: 101)
            try check(tuning.profile.fps == 5, "low power cap")
            tuning.conditions(thermal: .nominal, lowPower: false)
            tuning.select(quality, uptime: 102)
            let old = tuning.profile
            tuning.encoded(milliseconds: .nan, ageMilliseconds: 1, failed: true, uptime: 103)
            tuning.viewed(milliseconds: .infinity, ageMilliseconds: 1, uptime: 104)
            try check(tuning.profile == old && tuning.encodeMilliseconds == nil, "nonfinite feedback cannot poison controller")
        }
        var overloaded = LocalVideoTuning()
        for second in 1...20 { overloaded.encoded(milliseconds: 700, ageMilliseconds: 900, failed: false, uptime: Double(second)) }
        try check(overloaded.level == 4 && overloaded.profile.fps == 2, "sustained encoding load reaches bounded fallback")
        var frames = LocalVideoFrames()
        frames.prepare(); frames.activate(); frames.viewerRequest(uptime: 1)
        let ticket = frames.admit(at: .now, uptime: 1)!
        frames.selectQuality(.highQuality, uptime: 1.1)
        try check(!frames.complete(ticket, jpeg: Data([255,216,255,217]), width: 854, height: 480), "mode change discards old in-flight output")
        try check(frames.snapshot.drops.reconfigured == 1, "mode switch counted")
        frames.prepare()
        try check(frames.tuning.quality == .highQuality, "selected mode survives a new sharing session")
        try check(LocalVideoFrames.ViewerFeedback(headers: ["x-viewer-frame":"x:1","x-viewer-cost-ms":"NaN","x-viewer-age-ms":"1"]) == nil, "invalid receiver feedback ignored")
        var rejectedFrames = LocalVideoFrames()
        rejectedFrames.prepare(); rejectedFrames.activate()
        for uptime in [1.0, 3, 5] {
            rejectedFrames.viewerRequest(uptime: uptime)
            let ticket = rejectedFrames.admit(at: .now, uptime: uptime)!
            rejectedFrames.complete(ticket, jpeg: Data([255,216,255,217]), width: 854, height: 480)
            let feedback = LocalVideoFrames.ViewerFeedback(headers: ["x-viewer-frame":rejectedFrames.latest!.id,
                "x-viewer-cost-ms":"20", "x-viewer-age-ms":"1100", "x-viewer-status":"rejected"])!
            rejectedFrames.viewerRequest(uptime: uptime + 0.1, feedback: feedback)
        }
        try check(rejectedFrames.snapshot.viewerRejected == 3 && rejectedFrames.snapshot.viewerAcknowledged == 0,
                  "rejected frames never count as browser-decoded acknowledgements")
        try check(rejectedFrames.tuning.profile.fps == 10, "rejections trigger fallback even if no frame decodes")
        var power = LocalVideoTuning()
        power.select(.smooth, uptime: 0)
        try check(power.configuredMaximumFPS == 15 && power.throttleReason.contains("no FPS throttle"), "maximum is distinct from adaptive target")
        power.conditions(thermal: .nominal, lowPower: true)
        try check(power.profile.fps == 5 && power.targetChanges.last?.kind == "system", "low power can immediately target 5 without a thermal event")
        try check(power.targetChanges.last?.lowPower == true && power.targetChanges.last?.thermal == .nominal,
                  "resource evidence records the actual environment at the target change")
        power.conditions(thermal: .nominal, lowPower: false)
        try check(power.profile.fps == 5 && power.throttleReason.contains("Low Power Mode=on") && power.throttleReason.contains("retained after"),
                  "retained historical trigger survives the legacy generic recovery message")
        for index in 1...450 {
            let time = Double(index) / 15
            power.encoded(milliseconds: 7.2, ageMilliseconds: 68, failed: false, uptime: time)
            power.viewed(milliseconds: 13, ageMilliseconds: 68, uptime: time)
        }
        try check(power.profile.fps == 15 && power.throttleReason.contains("no FPS throttle"), "healthy measurements restore and retain 15 FPS")
        let recovered = power.targetChanges.filter { $0.kind == "recovery" }
        try check(recovered.map(\.toFPS) == [12, 15], "recovery history explains 5 to 12 to 15")
        var fair = LocalVideoTuning(); fair.select(.smooth, uptime: 0)
        fair.conditions(thermal: .fair, lowPower: false); fair.conditions(thermal: .nominal, lowPower: false)
        try check(fair.profile.fps == 5 && fair.targetChanges.last?.thermal == .fair && fair.throttleReason.contains("retained after"), "earlier fair state can retain 5 under current nominal state")
        for source in ["encoder", "browser", "age", "rejected", "failure"] {
            var trace = LocalVideoTuning(); trace.select(.smooth, uptime: 0)
            for second in 1...6 {
                let time = Double(second)
                switch source {
                case "encoder": trace.encoded(milliseconds: 90, ageMilliseconds: 68, failed: false, uptime: time)
                case "failure": trace.encoded(milliseconds: 7.2, ageMilliseconds: 68, failed: true, uptime: time)
                case "age": trace.viewed(milliseconds: 13, ageMilliseconds: 451, uptime: time)
                case "rejected": trace.viewed(milliseconds: 13, ageMilliseconds: 68, rejected: true, uptime: time)
                default: trace.viewed(milliseconds: 100, ageMilliseconds: 68, uptime: time)
                }
            }
            try check(trace.profile.fps == 5 && trace.thermal == .nominal && !trace.lowPower, "\(source) pressure can target 5 without CPU or heat evidence")
            let changes = trace.targetChanges.filter { $0.kind == "pressure" }
            try check(changes.map(\.toFPS) == [12, 5] && changes.allSatisfy { $0.pressureEvents == 3 && $0.evidence != nil }, "\(source) history retains measured pressure evidence")
        }
        var mixed = LocalVideoTuning(); mixed.select(.smooth, uptime: 0)
        mixed.encoded(milliseconds: 90, ageMilliseconds: 68, failed: false, uptime: 1)
        mixed.encoded(milliseconds: 7.2, ageMilliseconds: 68, failed: false, uptime: 1.1)
        mixed.encoded(milliseconds: 90, ageMilliseconds: 68, failed: false, uptime: 1.5)
        mixed.viewed(milliseconds: 100, ageMilliseconds: 68, uptime: 3)
        try check(mixed.profile.fps == 12 && mixed.targetChanges.last?.pressureEvents == 3, "mixed nonconsecutive pressure events accumulate under the existing policy")
        for index in 1...25 {
            mixed.conditions(thermal: .nominal, lowPower: true)
            mixed.conditions(thermal: .nominal, lowPower: false)
            mixed.select(.smooth, uptime: Double(index + 3))
        }
        try check(mixed.targetChanges.count == 20 && mixed.targetChanges.first!.id > 1, "target history is bounded")
        let exported = String(decoding: try JSONEncoder().encode(power.targetChanges), as: UTF8.self)
        try check(exported.contains("Low Power") && exported.contains("fromFPS") && exported.contains("toFPS"), "change evidence is exported for diagnosis")
        print("PASS adaptive quality: all profiles, slow browser vs fast encoder, pressure fallback, hysteresis/recovery, thermal/low power caps, invalid telemetry, mode change cleanup")
    }
    private static func check(_ value: Bool, _ message: String) throws {
        if !value {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            throw NSError(domain: "LocalVideoTuningTests", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}
