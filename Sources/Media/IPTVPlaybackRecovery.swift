import AVFoundation
import Foundation

/// Inspect structured error codes only. URLs, provider responses and credentials never
/// become UI text or diagnostic output.
struct IPTVPlaybackIssue: Equatable, Sendable {
    enum Kind: String, Sendable { case network, provider, authorization, missing, unsupported, security, localFile, unknown }
    let kind: Kind
    let httpStatus: Int?
    let diagnostic: String
    let canRetry: Bool

    var message: String {
        switch kind {
        case .network: "The stream connection was interrupted. Check Wi-Fi or mobile data, then tap Retry."
        case .provider: "The stream provider is temporarily unavailable\(httpStatus.map { " (HTTP \($0))" } ?? ""). Try again shortly."
        case .authorization: "The provider denied access to this stream. Check your subscription, regional availability, or import a fresh authorized link."
        case .missing: "The provider couldn’t find this stream. Retry or import an updated playlist."
        case .unsupported: "This stream’s format or codec isn’t supported by the iPhone player. Choose another channel or a compatible HLS version."
        case .security: "The stream’s connection doesn’t meet iOS security requirements. Use a valid HTTPS stream from the provider."
        case .localFile: "This local video could not be opened. Re-select it from Files. Local files are not retried automatically."
        case .unknown: "Playback was interrupted. Tap Retry to reconnect. If it happens again, check playback diagnostics in Settings."
        }
    }

    static func inspect(_ error: NSError?, httpStatus: Int? = nil, hadPlayback: Bool = false,
                        isLocalFile: Bool = false) -> Self {
        var errors: [NSError] = []
        var cursor = error
        for _ in 0..<8 {
            guard let current = cursor else { break }
            errors.append(current)
            cursor = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        let allowedDomains = [NSURLErrorDomain, AVFoundationErrorDomain, "CoreMediaErrorDomain", NSOSStatusErrorDomain]
        let codes = errors.map { "\(allowedDomains.contains($0.domain) ? $0.domain : "Other"):\($0.code)" }
        let status = httpStatus.flatMap { (400...599).contains($0) ? $0 : nil }
        let diagnostic = (codes.isEmpty ? "No structured error code" : codes.joined(separator: " → "))
            + (status.map { " · HTTP \($0)" } ?? "")
        func issue(_ kind: Kind, retry: Bool) -> Self {
            Self(kind: kind, httpStatus: status, diagnostic: diagnostic, canRetry: retry)
        }
        if errors.contains(where: {
            $0.domain == NSURLErrorDomain && [URLError.appTransportSecurityRequiresSecureConnection.rawValue,
                URLError.secureConnectionFailed.rawValue, URLError.serverCertificateUntrusted.rawValue,
                URLError.serverCertificateHasBadDate.rawValue].contains($0.code)
        }) { return issue(.security, retry: false) }
        if status == 401 || status == 403 || errors.contains(where: {
            $0.domain == AVFoundationErrorDomain && [AVError.contentIsNotAuthorized.rawValue,
                AVError.contentIsProtected.rawValue].contains($0.code)
        }) { return issue(.authorization, retry: false) }
        if errors.contains(where: {
            $0.domain == AVFoundationErrorDomain && [AVError.fileFormatNotRecognized.rawValue,
                AVError.decoderNotFound.rawValue, AVError.formatUnsupported.rawValue].contains($0.code)
        }) { return issue(.unsupported, retry: false) }
        if isLocalFile { return issue(.localFile, retry: false) }
        if status == 404 || status == 410 { return issue(.missing, retry: hadPlayback) }
        if let status, status == 408 || status == 429 || status >= 500 { return issue(.provider, retry: true) }
        if errors.contains(where: { $0.domain == NSURLErrorDomain }) { return issue(.network, retry: true) }
        // A single bounded recovery sequence also covers opaque AVFoundation/HLS failures.
        return issue(.unknown, retry: true)
    }
}

/// One recovery sequence per channel/user retry. Playing briefly does not replenish
/// the budget, so a broken stream cannot reconnect forever. Tokens invalidate delayed
/// callbacks after pause, stop, channel changes, or natural recovery.
struct IPTVPlaybackRecovery: Sendable {
    struct Attempt: Equatable, Sendable {
        let id: UUID
        let number: Int
        let delay: Double
    }
    static let maximumAttempts = 2
    private(set) var attempts = 0
    private(set) var pending: Attempt?
    private var handledItems = Set<UUID>()

    mutating func schedule(item: UUID, issue: IPTVPlaybackIssue) -> Attempt? {
        guard issue.canRetry, pending == nil, !handledItems.contains(item), attempts < Self.maximumAttempts else { return nil }
        handledItems.insert(item)
        attempts += 1
        let next = Attempt(id: UUID(), number: attempts, delay: attempts == 1 ? 1 : 3)
        pending = next
        return next
    }

    mutating func consume(_ attempt: Attempt) -> Bool {
        guard pending == attempt else { return false }
        pending = nil
        return true
    }

    mutating func cancelPending() { pending = nil }
    mutating func reset() { self = Self() }
}
