import AVFoundation
import Foundation

@main
struct IPTVPlaybackRecoveryTests {
    static func main() throws {
        let network = NSError(domain: NSURLErrorDomain, code: URLError.networkConnectionLost.rawValue,
                              userInfo: [NSLocalizedDescriptionKey: "https://private.invalid/live?password=secret"])
        let wrapped = NSError(domain: AVFoundationErrorDomain, code: AVError.failedToLoadMediaData.rawValue,
                              userInfo: [NSUnderlyingErrorKey: network])
        let issue = IPTVPlaybackIssue.inspect(wrapped)
        try check(issue.kind == .network && issue.canRetry, "recover nested transport failure")
        try check(!issue.message.contains("secret") && !issue.diagnostic.contains("private.invalid"), "never publish NSError descriptions or URLs")
        let injectedDomain = NSError(domain: "https://private.invalid/token", code: 17)
        try check(IPTVPlaybackIssue.inspect(injectedDomain).diagnostic == "Other:17", "sanitize untrusted error domains")

        for code in [401, 403] {
            let access = IPTVPlaybackIssue.inspect(nil, httpStatus: code)
            try check(access.kind == .authorization && !access.canRetry, "do not loop denied access")
        }
        for code in [408, 429, 500, 502, 503] {
            try check(IPTVPlaybackIssue.inspect(nil, httpStatus: code).canRetry, "retry temporary provider failure")
        }
        try check(!IPTVPlaybackIssue.inspect(nil, httpStatus: 404).canRetry, "missing initial manifest is actionable")
        try check(IPTVPlaybackIssue.inspect(nil, httpStatus: 404, hadPlayback: true).canRetry, "refresh after an expired live segment")
        for code in [AVError.decoderNotFound, .fileFormatNotRecognized, .formatUnsupported] {
            let unsupported = IPTVPlaybackIssue.inspect(NSError(domain: AVFoundationErrorDomain, code: code.rawValue))
            try check(unsupported.kind == .unsupported && !unsupported.canRetry, "unsupported codec is not a network retry")
        }
        for code in [URLError.appTransportSecurityRequiresSecureConnection, .serverCertificateUntrusted] {
            let security = IPTVPlaybackIssue.inspect(NSError(domain: NSURLErrorDomain, code: code.rawValue))
            try check(security.kind == .security && !security.canRetry, "preserve TLS and ATS restrictions")
        }

        var recovery = IPTVPlaybackRecovery()
        let firstItem = UUID()
        let first = try require(recovery.schedule(item: firstItem, issue: issue))
        try check(first.number == 1 && first.delay == 1, "first reconnect is delayed")
        try check(recovery.schedule(item: firstItem, issue: issue) == nil, "duplicate status/notification cannot enqueue twice")
        try check(recovery.schedule(item: UUID(), issue: issue) == nil, "only one pending retry")
        try check(recovery.consume(first), "consume scheduled retry once")
        try check(!recovery.consume(first), "cannot consume twice")
        try check(recovery.schedule(item: firstItem, issue: issue) == nil, "duplicate old-item failure stays deduplicated")
        let second = try require(recovery.schedule(item: UUID(), issue: issue))
        try check(second.number == 2 && second.delay > first.delay, "back off second attempt")
        recovery.cancelPending()
        try check(!recovery.consume(second), "pause/stop/natural recovery invalidate delayed work")
        try check(recovery.schedule(item: UUID(), issue: issue) == nil, "brief playing does not refill retry budget")
        recovery.reset()
        try check(!recovery.consume(first) && !recovery.consume(second), "channel change/reset invalidates every old token")
        try check(recovery.schedule(item: UUID(), issue: IPTVPlaybackIssue.inspect(nil, httpStatus: 403)) == nil,
                  "terminal errors consume no retry")
        try check(recovery.attempts == 0, "terminal errors do not consume budget")
        try check(recovery.schedule(item: UUID(), issue: issue)?.number == 1, "explicit retry/new channel starts a new sequence")
        print("PASS IPTV recovery: transient failures, live-segment refresh, deduplication, backoff, bounded retries, cancellation, terminal errors and diagnostic privacy")
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw NSError(domain: "IPTVPlaybackRecoveryTests", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    private static func require<T>(_ value: T?) throws -> T {
        guard let value else { throw NSError(domain: "IPTVPlaybackRecoveryTests", code: 2) }
        return value
    }
}
