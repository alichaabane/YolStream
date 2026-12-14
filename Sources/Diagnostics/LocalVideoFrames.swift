import Foundation

/// Pure state machine: no permission is inferred from a browser connection.
struct LocalVideoFrames: Sendable {
    enum State: String, Codable, Sendable { case stopped, choosing, active, cancelled, interrupted }
    struct Frame: Sendable {
        let session: String
        let sequence: Int
        let capturedAt: Date
        let uptime: TimeInterval
        let width: Int
        let height: Int
        let jpeg: Data
        let readyUptime: Double
        var id: String { "\(session):\(sequence)" }
    }
    struct Ticket: Equatable, Sendable {
        let session: String; let id: UUID; let capturedAt: Date; let uptime: TimeInterval
        let profile: LocalVideoTuning.Profile
    }
    struct Drops: Encodable, Sendable {
        var throttled = 0, encoderBusy = 0, noViewer = 0, staleSource = 0, staleOutput = 0, encoding = 0, reconfigured = 0
    }
    struct ViewerFeedback: Sendable {
        let frameID: String
        let costMilliseconds: Double
        let ageMilliseconds: Double
        let rejected: Bool
        let fetchMilliseconds: Double?
        let decodeMilliseconds: Double?
        init?(headers: [String: String]) {
            guard let id = headers["x-viewer-frame"], id.count <= 80,
                  let cost = headers["x-viewer-cost-ms"].flatMap(Double.init),
                  let age = headers["x-viewer-age-ms"].flatMap(Double.init),
                  cost.isFinite, age.isFinite, (0...10_000).contains(cost), (0...10_000).contains(age),
                  ["decoded", "rejected"].contains(headers["x-viewer-status"] ?? "decoded") else { return nil }
            frameID = id; costMilliseconds = cost; ageMilliseconds = age
            rejected = headers["x-viewer-status"] == "rejected"
            func metric(_ name: String) -> Double? {
                guard let value = headers[name].flatMap(Double.init), value.isFinite, (0...10_000).contains(value) else { return nil }
                return value
            }
            fetchMilliseconds = metric("x-viewer-fetch-ms"); decodeMilliseconds = metric("x-viewer-decode-ms")
        }
    }
    struct Snapshot: Encodable, Sendable {
        let state: State
        let session: String
        let captured: Int
        let encoded: Int
        let delivered: Int
        let dropped: Int
        let lastCapturedAt: Date?
        let lastDeliveredAt: Date?
        let width: Int?
        let height: Int?
        let lastEncodingError: String?
        let lastSourceError: String?
        let quality: LocalVideoQuality
        let targetFPS: Int
        let configuredMaximumFPS: Int
        let throttleReason: String
        let targetChanges: [LocalVideoTuning.TargetChange]
        let lastPressure: LocalVideoTuning.PressureEvidence?
        let pendingPressureEvents: Int
        let healthyRecoverySeconds: Double?
        let targetLongEdge: Int
        let jpegQuality: Double
        let adaptationReason: String
        let thermal: LocalVideoTuning.Thermal
        let lowPower: Bool
        let encodeMilliseconds: Double?
        let viewerMilliseconds: Double?
        let viewerAgeMilliseconds: Double?
        let sourceAgeMilliseconds: Double?
        let sendAgeMilliseconds: Double?
        let lastJPEGBytes: Int?
        let viewerAcknowledged: Int
        let viewerRejected: Int
        let unservedReplacements: Int
        let drops: Drops
        let pipeline: VideoPipelineProfile
    }
    static let maximumJPEGBytes = 512 * 1024
    static let maximumLongEdge = 1280
    static let freshness: TimeInterval = 1
    static let viewerIdleTimeout: TimeInterval = 2
    private(set) var tuning = LocalVideoTuning()
    private(set) var drops = Drops()
    private(set) var state = State.stopped
    private(set) var session = UUID().uuidString
    private(set) var accessToken = UUID().uuidString
    private(set) var latest: Frame?
    private(set) var captured = 0
    private(set) var encoded = 0
    private(set) var delivered = 0
    private(set) var dropped = 0
    private var pending: Ticket?
    private var deliveredSequence = 0
    private var lastCapturedAt: Date?
    private var lastDeliveredAt: Date?
    private var lastEncodingError: String?
    private var lastSourceError: String?
    private var lastViewerRequest: Double?
    private var lastAcknowledgedSequence = 0
    private var viewerAcknowledged = 0
    private var lastRejectedSequence = 0
    private var viewerRejected = 0
    private var sourceAgeMilliseconds: Double?
    private var sendAgeMilliseconds: Double?
    private var unservedReplacements = 0
    private var pipeline = VideoPipelineProfile()
    private var nextAdmission: Double?
    private var admissionFPS = 0

    mutating func captureLag(_ milliseconds: Double) { pipeline.captureLag.add(milliseconds) }
    mutating func httpSent(milliseconds: Double) { pipeline.httpSend.add(milliseconds) }
    mutating func frameSelected(_ frame: Frame, uptime: Double) { pipeline.frameWait.add((uptime - frame.readyUptime) * 1000) }
    mutating func revokeViewers() {
        accessToken = UUID().uuidString; session = UUID().uuidString
        latest = nil; pending = nil; lastViewerRequest = nil; nextAdmission = nil
        deliveredSequence = 0; lastAcknowledgedSequence = 0; lastRejectedSequence = 0
    }

    mutating func selectQuality(_ quality: LocalVideoQuality, uptime: Double) {
        tuning.select(quality, uptime: uptime)
        if pending != nil { dropped += 1; drops.reconfigured += 1 }
        pending = nil; latest = nil; nextAdmission = nil
    }
    mutating func conditions(thermal: LocalVideoTuning.Thermal, lowPower: Bool) { tuning.conditions(thermal: thermal, lowPower: lowPower) }
    mutating func viewerRequest(uptime: Double, feedback: ViewerFeedback? = nil) {
        guard state == .active, uptime.isFinite else { return }
        lastViewerRequest = uptime
        guard let feedback, let delimiter = feedback.frameID.lastIndex(of: ":"),
              String(feedback.frameID[..<delimiter]) == session,
              let sequence = Int(feedback.frameID[feedback.frameID.index(after: delimiter)...]),
              sequence > 0, sequence <= encoded else { return }
        if feedback.rejected {
            guard sequence > max(lastRejectedSequence, lastAcknowledgedSequence) else { return }
            lastRejectedSequence = sequence; viewerRejected += 1
        } else {
            guard sequence > lastAcknowledgedSequence, sequence <= deliveredSequence else { return }
            lastAcknowledgedSequence = sequence; viewerAcknowledged += 1
        }
        tuning.viewed(milliseconds: feedback.costMilliseconds, ageMilliseconds: feedback.ageMilliseconds,
                      rejected: feedback.rejected, uptime: uptime)
        if let value = feedback.fetchMilliseconds { pipeline.browserFetch.add(value) }
        if let value = feedback.decodeMilliseconds { pipeline.browserDecode.add(value) }
        pipeline.browserAge.add(feedback.ageMilliseconds)
    }

    struct SourceTiming { let date: Date; let uptime: TimeInterval }
    static func sourceTiming(timestamp: Double, hostTime: Double, date: Date, uptime: Double) -> SourceTiming? {
        let age = hostTime - timestamp
        guard timestamp.isFinite, hostTime.isFinite, uptime.isFinite,
              timestamp >= 0, age >= -0.05, age <= freshness else { return nil }
        return SourceTiming(date: date.addingTimeInterval(-max(0, age)), uptime: uptime - max(0, age))
    }
    mutating func rejectSource() {
        guard state == .active else { return }
        captured += 1; dropped += 1; drops.staleSource += 1
        lastSourceError = "Missing, invalid or stale capture timestamp"
    }

    mutating func prepare() {
        let selected = tuning.quality
        self = Self()
        tuning.select(selected, uptime: 0)
        state = .choosing
    }
    mutating func activate() { if state == .choosing { state = .active } }
    mutating func end(_ result: State = .stopped) {
        state = result
        latest = nil
        pending = nil
        lastViewerRequest = nil
        accessToken = UUID().uuidString
        // The old session cannot publish or count delivery after an end/restart.
        session = UUID().uuidString
    }
    mutating func admit(at date: Date, uptime: TimeInterval, encoderAvailable: Bool = true) -> Ticket? {
        guard state == .active else { return nil }
        captured += 1
        lastSourceError = nil
        lastCapturedAt = date
        guard uptime.isFinite else { dropped += 1; drops.staleSource += 1; return nil }
        guard pending == nil, encoderAvailable else { dropped += 1; drops.encoderBusy += 1; return nil }
        guard let lastViewerRequest, uptime - lastViewerRequest <= Self.viewerIdleTimeout else {
            dropped += 1; drops.noViewer += 1; return nil
        }
        let fps = tuning.profile.fps
        if fps != admissionFPS { nextAdmission = nil; admissionFPS = fps }
        guard nextAdmission.map({ uptime + 0.002 >= $0 }) ?? true else {
            dropped += 1; drops.throttled += 1; return nil
        }
        let interval = 1 / Double(fps)
        let due = nextAdmission ?? uptime
        // Keep a phase deadline rather than accumulating source callback/timer jitter.
        nextAdmission = uptime - due < interval ? due + interval : uptime + interval
        let ticket = Ticket(session: session, id: UUID(), capturedAt: date, uptime: uptime, profile: tuning.profile)
        pending = ticket
        return ticket
    }
    @discardableResult
    mutating func complete(_ ticket: Ticket, jpeg: Data?, width: Int, height: Int, error: String? = nil,
                           finishedUptime: Double? = nil, encodeMilliseconds: Double = 0,
                           timing: VideoPipelineProfile.Encoding? = nil) -> Bool {
        guard state == .active, pending == ticket, session == ticket.session else { return false }
        pending = nil
        let finish = finishedUptime ?? ticket.uptime
        if let timing {
            pipeline.workerQueue.add(timing.queue); pipeline.render.add(timing.render); pipeline.jpeg.add(timing.jpeg)
            pipeline.publish.add((finish - timing.completedUptime) * 1000)
        }
        let age = (finish - ticket.uptime) * 1000
        sourceAgeMilliseconds = age
        guard finish.isFinite, finish >= ticket.uptime, finish - ticket.uptime <= Self.freshness else {
            dropped += 1; drops.staleOutput += 1
            tuning.encoded(milliseconds: encodeMilliseconds, ageMilliseconds: max(0, age), failed: true, uptime: finish)
            return false
        }
        guard let jpeg, jpeg.count >= 4, jpeg.count <= Self.maximumJPEGBytes,
              jpeg.starts(with: [0xff, 0xd8]), jpeg.suffix(2) == Data([0xff, 0xd9]),
              width >= 2, height >= 2, max(width, height) <= ticket.profile.longEdge else {
            lastEncodingError = error ?? "Invalid or oversized JPEG output"
            dropped += 1; drops.encoding += 1
            tuning.encoded(milliseconds: encodeMilliseconds, ageMilliseconds: age, failed: true, uptime: finish)
            return false
        }
        lastEncodingError = nil
        tuning.encoded(milliseconds: encodeMilliseconds, ageMilliseconds: age, failed: false, uptime: finish)
        if let latest, latest.sequence > deliveredSequence { unservedReplacements += 1 }
        encoded += 1
        latest = Frame(session: session, sequence: encoded, capturedAt: ticket.capturedAt, uptime: ticket.uptime,
                       width: width, height: height, jpeg: jpeg, readyUptime: finish)
        return true
    }
    func frame(after cursor: String?, uptime: TimeInterval) -> Frame? {
        guard state == .active, let latest, latest.id != cursor,
              uptime >= latest.uptime, uptime - latest.uptime <= Self.freshness else { return nil }
        return latest
    }
    mutating func markDelivered(_ frame: Frame, at date: Date, uptime: TimeInterval) {
        guard state == .active, frame.session == session, frame.sequence > deliveredSequence,
              uptime >= frame.uptime, uptime - frame.uptime <= Self.freshness else { return }
        deliveredSequence = frame.sequence
        delivered += 1
        lastDeliveredAt = date
        sendAgeMilliseconds = (uptime - frame.uptime) * 1000
    }
    var snapshot: Snapshot {
        Snapshot(state: state, session: session, captured: captured, encoded: encoded, delivered: delivered,
                 dropped: dropped, lastCapturedAt: lastCapturedAt, lastDeliveredAt: lastDeliveredAt,
                 width: latest?.width, height: latest?.height, lastEncodingError: lastEncodingError, lastSourceError: lastSourceError,
                 quality: tuning.quality, targetFPS: tuning.profile.fps,
                 configuredMaximumFPS: tuning.configuredMaximumFPS, throttleReason: tuning.throttleReason,
                 targetChanges: tuning.targetChanges, lastPressure: tuning.lastPressure,
                 pendingPressureEvents: tuning.pendingPressureEvents, healthyRecoverySeconds: tuning.healthyRecoverySeconds,
                 targetLongEdge: tuning.profile.longEdge,
                 jpegQuality: tuning.profile.jpegQuality, adaptationReason: tuning.reason, thermal: tuning.thermal, lowPower: tuning.lowPower,
                 encodeMilliseconds: tuning.encodeMilliseconds, viewerMilliseconds: tuning.viewerMilliseconds, viewerAgeMilliseconds: tuning.viewerAgeMilliseconds,
                 sourceAgeMilliseconds: sourceAgeMilliseconds, sendAgeMilliseconds: sendAgeMilliseconds, lastJPEGBytes: latest?.jpeg.count,
                 viewerAcknowledged: viewerAcknowledged, viewerRejected: viewerRejected, unservedReplacements: unservedReplacements, drops: drops,
                 pipeline: pipeline)
    }
}
