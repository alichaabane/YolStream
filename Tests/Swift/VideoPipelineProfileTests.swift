import Foundation

@main
struct VideoPipelineProfileTests {
    static func main() throws {
        var summary = VideoPipelineProfile.Summary()
        for index in 0..<100 { summary.add(Double(index)) }
        summary.add(.nan); summary.add(-1); summary.add(.infinity)
        try check(summary.last == 99 && summary.mean == 67.5 && summary.p95 == 96, "bounded recent measurements and invalid sample rejection")
        try check(VideoProcessResources.cpuPercent(previousCPU: 5, cpu: 5.5, elapsed: 1) == 50, "one-core CPU calculation")
        try check(VideoProcessResources.cpuPercent(previousCPU: 5, cpu: 7, elapsed: 1) == 200, "multi-core CPU can exceed 100 percent")
        try check(VideoProcessResources.cpuPercent(previousCPU: 5, cpu: 4, elapsed: 1) == nil, "reset CPU counters are unavailable")
        var process = VideoProcessResources(); process.sample()
        #if canImport(Darwin)
        try check(process.snapshot.residentMiB.map { $0 > 0 } == true, "Darwin process resident memory")
        #else
        try check(process.snapshot.cpuPercent == nil && process.snapshot.residentMiB == nil, "unsupported host does not invent resource values")
        #endif
        let json = String(decoding: try JSONEncoder().encode(summary), as: UTF8.self)
        try check(!json.contains("samples") && json.contains("p95"), "raw sample buffers excluded from diagnostics")
        var frames = LocalVideoFrames()
        frames.prepare(); frames.activate(); frames.viewerRequest(uptime: 1); frames.captureLag(2)
        let ticket = frames.admit(at: .now, uptime: 1)!
        frames.complete(ticket, jpeg: Data([255,216,255,217]), width: 854, height: 480,
                        finishedUptime: 1.01, encodeMilliseconds: 7,
                        timing: .init(queue: 1, render: 3, jpeg: 4, completedUptime: 1.009))
        let frame = frames.latest!
        frames.frameSelected(frame, uptime: 1.02); frames.httpSent(milliseconds: 5)
        frames.markDelivered(frame, at: .now, uptime: 1.03)
        frames.viewerRequest(uptime: 1.04, feedback: LocalVideoFrames.ViewerFeedback(headers: ["x-viewer-frame":frame.id,
            "x-viewer-cost-ms":"7", "x-viewer-age-ms":"30", "x-viewer-fetch-ms":"3", "x-viewer-decode-ms":"4"]))
        let profile = frames.snapshot.pipeline
        try check(profile.captureLag.last == 2 && profile.render.last == 3 && profile.jpeg.last == 4 && profile.workerQueue.last == 1, "capture/encoding stages retained")
        try check(profile.httpSend.last == 5 && profile.browserFetch.last == 3 && profile.browserDecode.last == 4, "HTTP and browser stages retained")
        try check(abs((profile.publish.last ?? 0) - 1) < 0.001 && abs((profile.frameWait.last ?? 0) - 10) < 0.001, "publish and request-wait latency separated")
        print("PASS pipeline measurements: bounded mean/p95, invalid samples, CPU deltas, unavailable-host behavior, diagnostic serialization")
    }
    private static func check(_ value: Bool, _ message: String) throws {
        if !value { throw NSError(domain: "VideoPipelineProfileTests", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
}
