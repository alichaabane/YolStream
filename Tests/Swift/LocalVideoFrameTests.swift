import Foundation

@main
struct LocalVideoFrameTests {
    static func main() throws {
        // Marker-only fixture for the state machine. Real JPEG encoding is tested separately on macOS.
        let jpeg = Data([0xff, 0xd8, 0xff, 0xd9])
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let timing = try required(LocalVideoFrames.sourceTiming(timestamp: 9.5, hostTime: 10, date: date, uptime: 100))
        try check(timing.date == date.addingTimeInterval(-0.5) && timing.uptime == 99.5, "capture time derives from source PTS, not arrival")
        try check(LocalVideoFrames.sourceTiming(timestamp: 1, hostTime: 10, date: date, uptime: 100) == nil, "old queued sample cannot appear fresh after resume")
        try check(LocalVideoFrames.sourceTiming(timestamp: .nan, hostTime: 10, date: date, uptime: 100) == nil, "missing source time rejected")
        try check(LocalVideoFrames.sourceTiming(timestamp: 20, hostTime: 10, date: date, uptime: 100) == nil, "future source time rejected")
        var frames = LocalVideoFrames()
        try check(frames.admit(at: date, uptime: 0) == nil, "no frame before capture permission")
        frames.prepare()
        let token = frames.accessToken
        try check(frames.admit(at: date, uptime: 0) == nil, "picker pending is not capture active")
        frames.activate()
        frames.rejectSource()
        try check(frames.snapshot.lastSourceError != nil && frames.latest == nil, "bad source timestamp recorded without publishing")
        try check(frames.admit(at: date, uptime: 0) == nil && frames.snapshot.drops.noViewer == 1, "no JPEG work without recent viewer demand")
        frames.viewerRequest(uptime: 1)
        let first = try required(frames.admit(at: date, uptime: 1))
        try check(frames.admit(at: date, uptime: 2) == nil, "one encoding job maximum")
        try check(frames.complete(first, jpeg: jpeg, width: 854, height: 480), "accepted output")
        let frame = try required(frames.latest)
        try check(frame.sequence == 1 && frame.capturedAt == date, "source sequence and capture timestamp")
        try check(frames.admit(at: date, uptime: 1.02) == nil, "FPS throttle")
        try check(frames.frame(after: frame.id, uptime: 2) == nil, "same frame not fresh")
        try check(frames.frame(after: nil, uptime: 5) == nil, "stale frames not served")
        frames.markDelivered(frame, at: date.addingTimeInterval(5), uptime: 6)
        try check(frames.delivered == 0, "slow delivery beyond freshness window not counted")
        frames.markDelivered(frame, at: date.addingTimeInterval(1), uptime: 2)
        frames.markDelivered(frame, at: date.addingTimeInterval(2), uptime: 3)
        try check(frames.delivered == 1 && frames.snapshot.lastDeliveredAt == date.addingTimeInterval(1), "duplicate delivery ignored")
        let feedback = try required(LocalVideoFrames.ViewerFeedback(headers: ["x-viewer-frame":frame.id,"x-viewer-cost-ms":"30","x-viewer-age-ms":"50"]))
        frames.viewerRequest(uptime: 2.1, feedback: feedback)
        frames.viewerRequest(uptime: 2.2, feedback: feedback)
        try check(frames.snapshot.viewerAcknowledged == 1 && frames.snapshot.viewerMilliseconds == 30, "browser decode feedback counted once per delivered frame")
        let forged = try required(LocalVideoFrames.ViewerFeedback(headers: ["x-viewer-frame":"other:1","x-viewer-cost-ms":"900","x-viewer-age-ms":"900"]))
        frames.viewerRequest(uptime: 2.3, feedback: forged)
        try check(frames.snapshot.viewerAcknowledged == 1, "foreign session cannot change tuning")
        frames.viewerRequest(uptime: 3)
        let slow = try required(frames.admit(at: date.addingTimeInterval(3), uptime: 3))
        frames.end(.interrupted)
        try check(frames.latest == nil && frames.accessToken != token, "stop clears image and revokes token")
        try check(!frames.complete(slow, jpeg: jpeg, width: 480, height: 854), "old encoder completion cannot resurrect a stopped stream")
        frames.prepare(); frames.activate()
        frames.viewerRequest(uptime: 4)
        try check(frames.admit(at: date, uptime: 4, encoderAvailable: false) == nil, "old encoder still busy across restart")
        try check(frames.dropped == 1, "busy restart frame dropped without queuing")
        let portrait = try required(frames.admit(at: date, uptime: 5))
        try check(frames.complete(portrait, jpeg: jpeg, width: 480, height: 854), "portrait frame accepted")
        try check(frames.snapshot.width == 480 && frames.snapshot.height == 854, "orientation dimensions preserved")
        frames.markDelivered(frame, at: date, uptime: 6)
        try check(frames.delivered == 0, "old session delivery ignored")
        let invalid = try required(frames.admit(at: date, uptime: 6))
        try check(!frames.complete(invalid, jpeg: Data(repeating: 0, count: LocalVideoFrames.maximumJPEGBytes + 1), width: 854, height: 480), "oversized frame rejected")
        try check(frames.snapshot.lastEncodingError != nil, "encoder failure remains diagnosable separately from capture")
        try check(frames.latest?.sequence == 1, "invalid output leaves only newest valid frame")
        frames.end(.cancelled)
        try check(frames.snapshot.state == .cancelled && frames.latest == nil, "permission cancellation remains distinct")
        var highRate = LocalVideoFrames()
        highRate.prepare(); highRate.activate()
        for index in 0..<120 {
            let uptime = Double(index) / 60
            highRate.viewerRequest(uptime: uptime)
            if let ticket = highRate.admit(at: date.addingTimeInterval(uptime), uptime: uptime) {
                highRate.complete(ticket, jpeg: jpeg, width: 854, height: 480)
            }
        }
        try check(highRate.captured == 120 && highRate.encoded == 24 && highRate.dropped == 96,
                  "60 FPS system input is paced at 12 FPS without SCStream rate controls")
        try check(highRate.snapshot.drops.throttled == 96 && highRate.snapshot.drops.encoderBusy == 0, "planned pacing is separate from encoder pressure")
        highRate.viewerRequest(uptime: 3)
        let outdated = try required(highRate.admit(at: date, uptime: 3))
        try check(!highRate.complete(outdated, jpeg: jpeg, width: 854, height: 480, finishedUptime: 4.1), "slow encoder output discarded instead of queued")
        try check(highRate.snapshot.drops.staleOutput == 1, "stale encoder output has its own drop reason")
        try check(highRate.admit(at: date, uptime: 7) == nil && highRate.snapshot.drops.noViewer == 1, "disconnected viewer stops JPEG work after idle deadline")
        print("PASS local video frame state: permission gates, latest-frame delivery, sequencing, throttle/backpressure, tokens, timestamps, stale/duplicate suppression and cleanup")
    }
    private static func required<T>(_ value: T?) throws -> T {
        guard let value else { throw NSError(domain: "LocalVideoFrameTests.required", code: 1) }
        return value
    }
    private static func check(_ value: Bool, _ message: String) throws {
        if !value {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            throw NSError(domain: "LocalVideoFrameTests", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}
